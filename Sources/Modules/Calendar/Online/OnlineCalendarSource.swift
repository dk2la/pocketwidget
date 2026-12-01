import Foundation
import OSLog
import SwiftUI

/// One connected online account as a calendar source: its provider's
/// calendar API (`OnlineCalendarClient`) in the service's terms. Calendar
/// and event identifiers are qualified with the account id, so they never
/// collide with the system calendars or another account.
///
/// Status follows what the provider last said: a refused access
/// (`.accessRevoked`) turns the account to `.needsSignInAgain` until
/// `signedInAgain()`; an unreachable provider shows `.unreachable` until
/// the next request goes through. The calendars and events loaded last
/// stay in memory either way, so the agenda keeps working offline and while
/// the account waits for a new sign-in. Nothing is written to disk.
///
/// Observable so a screen reading `status` (through the service or
/// `CalendarAccounts`) follows it.
@MainActor
@Observable
final class OnlineCalendarSource: CalendarSource {
    let account: CalendarAccount
    var id: String { account.id }
    /// Changed only through `setStatus`, which tells the service.
    private(set) var status: CalendarSourceStatus = .ready
    private(set) var calendars: [CalendarInfo] = []
    @ObservationIgnored var onChange: (() -> Void)?

    /// The provider's own description of the calendars, by provider id.
    @ObservationIgnored private var remoteCalendars: [String: RemoteCalendar] = [:]
    /// The last answers per provider calendar id, oldest range first.
    @ObservationIgnored private var loaded: [String: [(range: DateInterval, events: [CalendarEvent])]] = [:]
    private static let rememberedRanges = 6
    /// When the calendar list was last fetched; nil forces the next fetch.
    @ObservationIgnored private var listLoadedAt: Date?
    static let calendarListMaxAge: TimeInterval = 5 * 60
    @ObservationIgnored private let client: any OnlineCalendarClient
    /// Days of all-day events and of drafts begin at its midnights.
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "calendar")

    /// - Parameters:
    ///   - calendar: the zone all-day events are local days in.
    init(
        account: CalendarAccount,
        client: any OnlineCalendarClient,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.account = account
        self.client = client
        self.calendar = calendar
        self.now = now
    }

    /// The primary calendar when it accepts events.
    var defaultCalendarID: String? {
        guard let primary = remoteCalendars.values.first(where: { $0.isPrimary && $0.isWritable }) else { return nil }
        return qualified(primary.id)
    }

    // MARK: - Calendars

    /// The service asks on every load, month steps included; the list
    /// rarely changes, so it is fetched again only once it is a few minutes
    /// old, or while the account is not ready (to find out it is back).
    func reloadCalendars() async {
        guard status != .needsSignInAgain else { return }
        if status == .ready, let loadedAt = listLoadedAt,
           now().timeIntervalSince(loadedAt) < Self.calendarListMaxAge {
            return
        }
        do {
            let list = try await client.calendars()
            remoteCalendars = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            calendars = list.map(info)
            listLoadedAt = now()
            succeeded()
        } catch {
            failed(error, doing: "calendar list")
        }
    }

    /// A new sign-in for the account went through (its key is already
    /// replaced): back to ready, everything fetched afresh.
    func signedInAgain() {
        listLoadedAt = nil
        if status == .ready {
            onChange?()
        } else {
            setStatus(.ready)
        }
    }

    private func info(_ remote: RemoteCalendar) -> CalendarInfo {
        CalendarInfo(
            id: qualified(remote.id),
            title: remote.title,
            sourceTitle: account.address,
            color: Self.color(hex: remote.colorHex),
            sourceID: id,
            isWritable: remote.isWritable
        )
    }

    // MARK: - Events

    /// Asks the provider for every requested calendar at once. A calendar
    /// whose request failed contributes the events it gave last time.
    func events(in range: DateInterval, calendarIDs: Set<String>) async -> [CalendarEvent] {
        let order = calendars.compactMap { CalendarSourceID.providerID(of: $0.id, in: id) }
        let wanted = calendarIDs
            .compactMap { CalendarSourceID.providerID(of: $0, in: id) }
            .sorted { (order.firstIndex(of: $0) ?? .max, $0) < (order.firstIndex(of: $1) ?? .max, $1) }
        // Access is gone: no request could succeed, the provider is not
        // asked again until the person signs in again.
        guard status != .needsSignInAgain else { return remembered(wanted, in: range) }

        let answers = await fetch(wanted, in: range)
        var events: [CalendarEvent] = []
        var failures: [Error] = []
        for calendarID in wanted {
            switch answers[calendarID] {
            case .success(let remote):
                let mapped = remote.map(event)
                remember(mapped, of: calendarID, in: range)
                events += mapped
            case .failure(let error):
                failures.append(error)
                events += remembered([calendarID], in: range)
            case nil:
                break
            }
        }
        if failures.isEmpty {
            succeeded()
        } else {
            let revoked = failures.contains { ($0 as? OnlineCalendarError) == .accessRevoked }
            failed(revoked ? OnlineCalendarError.accessRevoked : failures[0], doing: "events")
        }
        log.info("""
        \(self.account.provider.name, privacy: .public) events: calendars=\(wanted.count, privacy: .public) \
        failed=\(failures.count, privacy: .public) events=\(events.count, privacy: .public)
        """)
        return events
    }

    private func fetch(_ calendarIDs: [String], in range: DateInterval) async -> [String: Result<[RemoteEvent], Error>] {
        let client = client
        return await withTaskGroup(of: (String, Result<[RemoteEvent], Error>).self) { group in
            for calendarID in calendarIDs {
                group.addTask {
                    do {
                        return (calendarID, .success(try await client.events(calendarID: calendarID, in: range)))
                    } catch {
                        return (calendarID, .failure(error))
                    }
                }
            }
            var answers: [String: Result<[RemoteEvent], Error>] = [:]
            for await (calendarID, answer) in group {
                answers[calendarID] = answer
            }
            return answers
        }
    }

    // MARK: - Last loaded events

    /// Keeps a calendar's answer for a range, a few ranges per calendar
    /// (the months stepped through lately).
    private func remember(_ events: [CalendarEvent], of calendarID: String, in range: DateInterval) {
        var ranges = loaded[calendarID] ?? []
        ranges.removeAll { $0.range == range }
        ranges.append((range, events))
        loaded[calendarID] = Array(ranges.suffix(Self.rememberedRanges))
    }

    /// What the calendars gave last time for anything overlapping `range`.
    private func remembered(_ calendarIDs: [String], in range: DateInterval) -> [CalendarEvent] {
        var seen = Set<String>()
        return calendarIDs.flatMap { calendarID in
            (loaded[calendarID] ?? []).reversed().flatMap(\.events).filter { event in
                event.end > range.start && event.start < range.end && seen.insert(event.id).inserted
            }
        }
    }

    private func event(_ remote: RemoteEvent) -> CalendarEvent {
        let info = remoteCalendars[remote.calendarID]
        let id = qualified(EventReference(calendarID: remote.calendarID, eventID: remote.id).encoded)
        return CalendarEvent(
            id: id,
            title: CalendarService.nonEmpty(remote.title) ?? "(No title)",
            start: remote.start,
            end: remote.end,
            isAllDay: remote.isAllDay,
            color: Self.color(hex: info?.colorHex),
            joinURL: remote.joinURL,
            location: remote.location,
            notes: remote.notes,
            url: remote.url,
            calendarTitle: info?.title ?? "",
            calendarIdentifier: qualified(remote.calendarID),
            attendees: remote.attendees,
            // Someone else's invite can only be answered, and a read-only
            // calendar (holidays, a shared one) takes no changes at all.
            isEditable: (info?.isWritable ?? false) && remote.isOwn,
            eventIdentifier: id,
            sourceID: self.id,
            pageURL: remote.pageURL
        )
    }

    // MARK: - Writing

    /// Creates the event in the picked calendar, or edits this occurrence
    /// in the calendar it already lives in: moving an event between
    /// calendars is not offered, so a calendar picked for an edit is
    /// ignored.
    func save(_ draft: EventDraft) async throws -> CalendarEvent {
        guard status != .needsSignInAgain else { throw CalendarSourceError.unavailable(.needsSignInAgain) }
        let remoteDraft = remoteDraft(of: draft)
        let saved: RemoteEvent
        do {
            if let eventID = draft.id {
                guard let reference = reference(of: eventID) else { throw CalendarSourceError.eventNotFound }
                saved = try await client.update(eventID: reference.eventID, calendarID: reference.calendarID, with: remoteDraft)
            } else {
                guard let calendarID = CalendarSourceID.providerID(of: draft.calendarIdentifier, in: id),
                      remoteCalendars[calendarID]?.isWritable == true
                else { throw CalendarSourceError.noWritableCalendar }
                saved = try await client.create(remoteDraft, calendarID: calendarID)
            }
        } catch {
            throw writeError(error)
        }
        succeeded()
        log.info("\(self.account.provider.name, privacy: .public) saved event new=\(draft.id == nil, privacy: .public)")
        return event(saved)
    }

    /// Removes this occurrence only.
    func delete(_ event: CalendarEvent) async throws {
        guard status != .needsSignInAgain else { throw CalendarSourceError.unavailable(.needsSignInAgain) }
        guard let reference = reference(of: event.eventIdentifier) else { throw CalendarSourceError.eventNotFound }
        do {
            try await client.delete(eventID: reference.eventID, calendarID: reference.calendarID)
        } catch {
            throw writeError(error)
        }
        succeeded()
        // Offline right after, the deleted event must not come back.
        for (calendarID, ranges) in loaded {
            loaded[calendarID] = ranges.map { ($0.range, $0.events.filter { $0.id != event.id }) }
        }
        log.info("\(self.account.provider.name, privacy: .public) deleted event")
    }

    private func reference(of eventIdentifier: String) -> EventReference? {
        CalendarSourceID.providerID(of: eventIdentifier, in: id).flatMap(EventReference.init(encoded:))
    }

    /// The form in the client's terms. An all-day draft holds its first
    /// and last day (any time of day); the client wants both as local
    /// midnights, the last day inclusive — not the service's stored range,
    /// which ends a second before the next midnight.
    private func remoteDraft(of draft: EventDraft) -> RemoteEventDraft {
        let start = draft.isAllDay ? calendar.startOfDay(for: draft.start) : draft.start
        let end = draft.isAllDay ? calendar.startOfDay(for: max(draft.start, draft.end)) : draft.end
        return RemoteEventDraft(
            title: draft.trimmedTitle,
            start: start,
            end: end,
            isAllDay: draft.isAllDay,
            location: CalendarService.nonEmpty(draft.location),
            notes: CalendarService.nonEmpty(draft.notes),
            url: CalendarService.nonEmpty(draft.url).flatMap(URL.init(string:)),
            timeZone: calendar.timeZone.identifier
        )
    }

    /// A write failure in the form's terms. The provider's own refusal
    /// keeps its words; a refusal or a missing event proves the provider
    /// is reachable.
    private func writeError(_ error: Error) -> CalendarSourceError {
        switch error {
        case let error as CalendarSourceError:
            return error
        case OnlineCalendarError.rejected(let reason):
            succeeded()
            return .rejected(reason)
        case OnlineCalendarError.notFound:
            succeeded()
            return .eventNotFound
        case OnlineCalendarError.changedElsewhere:
            succeeded()
            return .changedElsewhere
        case OnlineCalendarError.accessRevoked:
            failed(error, doing: "write")
            return .unavailable(.needsSignInAgain)
        default:
            failed(OnlineCalendarError.unreachable, doing: "write")
            return .unavailable(.unreachable)
        }
    }

    func pageURL(for event: CalendarEvent) -> URL? {
        event.pageURL
    }

    // MARK: - Status

    private func setStatus(_ new: CalendarSourceStatus) {
        guard new != status else { return }
        status = new
        log.info("\(self.account.provider.name, privacy: .public) account status: \(String(describing: new), privacy: .public)")
        onChange?()
    }

    private func succeeded() {
        if status == .unreachable { setStatus(.ready) }
    }

    /// Only a refusal for good asks for a new sign-in; anything else proves
    /// nothing about the access and is retried on the next refresh.
    private func failed(_ error: Error, doing what: String) {
        switch error {
        case OnlineCalendarError.accessRevoked:
            setStatus(.needsSignInAgain)
        case OnlineCalendarError.unreachable:
            if status == .ready { setStatus(.unreachable) }
        default:
            log.error("\(self.account.provider.name, privacy: .public) \(what, privacy: .public) failed")
        }
    }

    // MARK: - Identifiers and colours

    private func qualified(_ providerID: String) -> String {
        CalendarSourceID.qualified(providerID, in: id)
    }

    /// The calendar's colour at the provider; a calm blue when it gives none.
    static func color(hex: String?) -> Color {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else {
            return .blue
        }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Which occurrence an online event identifier names: the provider's
/// calendar and event ids. Both are needed to edit or delete it, and the
/// same event id may appear in two calendars of one account (a shared
/// meeting), so the pair is what keeps the identifier unique.
struct EventReference: Equatable {
    let calendarID: String
    let eventID: String

    /// A control character no provider puts in its ids.
    private static let separator: Character = "\u{1F}"

    var encoded: String { "\(calendarID)\(Self.separator)\(eventID)" }

    init(calendarID: String, eventID: String) {
        self.calendarID = calendarID
        self.eventID = eventID
    }

    init?(encoded: String) {
        guard let index = encoded.firstIndex(of: Self.separator) else { return nil }
        calendarID = String(encoded[..<index])
        eventID = String(encoded[encoded.index(after: index)...])
    }
}
