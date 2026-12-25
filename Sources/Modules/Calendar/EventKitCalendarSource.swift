import AppKit
import EventKit
import OSLog
import SwiftUI

/// The calendars configured in the system (iCloud, Google, Exchange, …),
/// read and written through EventKit. Its calendar and event identifiers
/// are EventKit's own, unqualified, so the visibility choice stored before
/// calendar sources existed keeps working. It also owns the system calendar
/// permission.
@MainActor
final class EventKitCalendarSource: CalendarSource, CalendarPermission {
    let id = CalendarSourceID.eventKit
    private(set) var calendars: [CalendarInfo] = []
    var onChange: (() -> Void)?

    private let store = EKEventStore()
    private var changeNote: Task<Void, Never>?
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "calendar")
    /// Turns an all-day draft into whole days.
    private let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.storeChanged() }
        }
    }

    /// A syncing account posts dozens of notes in a row, and each one costs
    /// a full load: the ones close together are passed on as one.
    private func storeChanged() {
        guard changeNote == nil else { return }
        changeNote = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.changeNote = nil
            self?.onChange?()
        }
    }

    /// The current answer, without asking: the question itself is put by
    /// the welcome tour's calendar page or the module's own button.
    var status: CalendarSourceStatus {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess ? .ready : .needsPermission
    }

    var wasRefused: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .notDetermined: false
        default: true
        }
    }

    var defaultCalendarID: String? {
        guard status == .ready,
              let preferred = store.defaultCalendarForNewEvents,
              preferred.allowsContentModifications
        else { return nil }
        return preferred.calendarIdentifier
    }

    func requestAccess() async {
        // Only an unanswered question puts up the consent dialog, which
        // must show above Pocket's panels.
        let asks = EKEventStore.authorizationStatus(for: .event) == .notDetermined
        let yield = asks ? PanelHold.shared.beginYield() : nil
        defer { yield.map(PanelHold.shared.end) }
        do {
            let granted = try await store.requestFullAccessToEvents()
            log.info("calendar permission granted=\(granted, privacy: .public)")
        } catch {
            log.error("calendar permission request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - CalendarSource

    func reloadCalendars() async {
        guard status == .ready else {
            calendars = []
            return
        }
        calendars = store.calendars(for: .event).map { calendar in
            CalendarInfo(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                sourceTitle: calendar.source?.title ?? "Local",
                color: Color(nsColor: calendar.color ?? .systemBlue),
                sourceID: id,
                isWritable: calendar.allowsContentModifications
            )
        }
    }

    /// Every occurrence in `range`; duplicates across calendars are left
    /// for the service, which removes them across all sources.
    func events(in range: DateInterval, calendarIDs: Set<String>) async -> [CalendarEvent] {
        guard status == .ready else { return [] }
        let active = store.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !active.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: active)
        return store.events(matching: predicate).compactMap { event in
            event.startDate == nil ? nil : makeEvent(from: event)
        }
    }

    /// Writes the form into EventKit — a fresh `EKEvent` for a new one, the
    /// stored occurrence for an edit.
    func save(_ draft: EventDraft) async throws -> CalendarEvent {
        guard status == .ready else { throw CalendarSourceError.unavailable }
        let event: EKEvent
        if let id = draft.id {
            guard let existing = store.event(withIdentifier: id) else {
                throw CalendarSourceError.eventNotFound
            }
            event = existing
        } else {
            event = EKEvent(eventStore: store)
        }
        // Only a writable calendar may be chosen; an edited event keeps its
        // calendar when the picked one has vanished.
        if let picked = store.calendar(withIdentifier: draft.calendarIdentifier),
           picked.allowsContentModifications {
            event.calendar = picked
        } else if draft.id == nil {
            guard let fallback = store.defaultCalendarForNewEvents,
                  fallback.allowsContentModifications
            else { throw CalendarSourceError.noWritableCalendar }
            event.calendar = fallback
        }
        event.title = draft.trimmedTitle
        event.isAllDay = draft.isAllDay
        (event.startDate, event.endDate) = draft.storedRange(in: calendar)
        event.location = draft.location.nonBlank
        event.notes = draft.notes.nonBlank
        event.url = draft.url.nonBlank.flatMap { URL(string: $0) }

        try store.save(event, span: .thisEvent, commit: true)
        log.info("saved event \(event.eventIdentifier ?? "?", privacy: .public) new=\(draft.id == nil, privacy: .public)")
        return makeEvent(from: event)
    }

    /// Removes this occurrence only.
    func delete(_ event: CalendarEvent) async throws {
        guard status == .ready else { throw CalendarSourceError.unavailable }
        guard let stored = store.event(withIdentifier: event.eventIdentifier) else {
            throw CalendarSourceError.eventNotFound
        }
        try store.remove(stored, span: .thisEvent, commit: true)
        log.info("deleted event \(event.eventIdentifier, privacy: .public)")
    }

    func pageURL(for event: CalendarEvent) -> URL? {
        let identifier = event.eventIdentifier
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.eventIdentifier
        return URL(string: "ical://ekevent/\(identifier)")
    }

    // MARK: - Mapping

    /// Snapshot of an `EKEvent` as a plain value — built here, on the main
    /// actor, so views never touch EventKit objects.
    private func makeEvent(from event: EKEvent) -> CalendarEvent {
        let start = event.startDate ?? Date()
        let organizer = event.organizer
        // Someone else's invite is answered, not rewritten — Calendar.app
        // refuses the edit too.
        let isOwn = organizer?.isCurrentUser ?? true
        return CalendarEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "(No title)",
            start: start,
            end: event.endDate ?? start,
            isAllDay: event.isAllDay,
            color: Color(nsColor: event.calendar.color ?? .systemBlue),
            joinURL: Self.meetingURL(for: event),
            location: event.location?.nonBlank,
            notes: event.notes?.nonBlank,
            url: event.url,
            calendarTitle: event.calendar.title,
            calendarIdentifier: event.calendar.calendarIdentifier,
            attendees: (event.attendees ?? []).map { Self.attendee(from: $0, organizer: organizer) },
            isEditable: event.calendar.allowsContentModifications && isOwn,
            eventIdentifier: event.eventIdentifier ?? "",
            sourceID: id
        )
    }

    private static func attendee(from participant: EKParticipant, organizer: EKParticipant?) -> CalendarEvent.Attendee {
        let status: CalendarEvent.Attendee.Status = switch participant.participantStatus {
        case .accepted, .completed, .inProcess: .accepted
        case .declined: .declined
        case .tentative, .delegated: .tentative
        case .pending: .pending
        default: .unknown
        }
        let email = Self.email(of: participant)
        return CalendarEvent.Attendee(
            name: participant.name ?? "",
            email: email,
            status: status,
            isOrganizer: organizer.map {
                $0.url == participant.url || (email != nil && email == Self.email(of: $0))
            } ?? false,
            isCurrentUser: participant.isCurrentUser
        )
    }

    /// `mailto:someone@host` → `someone@host`; anything else is not an email.
    private static func email(of participant: EKParticipant) -> String? {
        let url = participant.url
        guard url.scheme?.lowercased() == "mailto" else { return nil }
        let address = url.absoluteString.dropFirst("mailto:".count)
        return address.isEmpty ? nil : String(address)
    }

    /// Zoom/Meet/Teams links live either in the event URL or somewhere in the
    /// notes — check both so the user can join with one click.
    private static func meetingURL(for event: EKEvent) -> URL? {
        if let url = event.url, url.scheme?.hasPrefix("http") == true { return url }
        guard let notes = event.notes else { return nil }
        return linkDetector?.firstMatch(in: notes, range: NSRange(notes.startIndex..., in: notes))?.url
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}
