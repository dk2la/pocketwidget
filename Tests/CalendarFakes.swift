import Foundation
import SwiftUI

/// A scripted calendar source for `CalendarService` tests: answers with the
/// calendars and events it was given, records what the service asked of it,
/// and lets a test change its status the way a real source would.
@MainActor
final class FakeCalendarSource: CalendarSource, CalendarPermission {
    let id: String
    var status: CalendarSourceStatus {
        didSet { if status != oldValue { onChange?() } }
    }
    private(set) var calendars: [CalendarInfo] = []
    var defaultCalendarID: String?
    var onChange: (() -> Void)?

    /// What `reloadCalendars()` hands out next.
    var scriptedCalendars: [CalendarInfo]
    /// Every event the source holds; `events(in:calendarIDs:)` filters them.
    var storedEvents: [CalendarEvent]
    /// Thrown by the next save or delete, when set.
    var failure: CalendarSourceError?
    /// How long each next events request takes to answer, in order — a
    /// slow account. Empty answers at once.
    var answerDelays: [Duration] = []

    /// Permission (system source only): what the question answers.
    var refused = false
    var grantsOnRequest = true

    private(set) var reloadCount = 0
    private(set) var eventRequests: [(range: DateInterval, calendarIDs: Set<String>)] = []
    private(set) var savedDrafts: [EventDraft] = []
    private(set) var deletedEvents: [CalendarEvent] = []
    private(set) var accessRequests = 0

    /// Calls of any kind: reloads, event fetches, saves and deletes.
    var callCount: Int { reloadCount + eventRequests.count + savedDrafts.count + deletedEvents.count }

    init(
        id: String,
        status: CalendarSourceStatus = .ready,
        calendars: [CalendarInfo] = [],
        events: [CalendarEvent] = []
    ) {
        self.id = id
        self.status = status
        scriptedCalendars = calendars
        storedEvents = events
    }

    /// What a real source does on a store-changed note: tells the service
    /// to load again. `scriptedCalendars` then holds the store's new list.
    func storeChanged() {
        onChange?()
    }

    func resetCounts() {
        reloadCount = 0
        eventRequests = []
        savedDrafts = []
        deletedEvents = []
    }

    // MARK: CalendarSource

    func reloadCalendars() async {
        reloadCount += 1
        // Like a real source: an account that cannot be reached keeps the
        // calendars it last listed.
        guard status == .ready else { return }
        calendars = scriptedCalendars
    }

    func events(in range: DateInterval, calendarIDs: Set<String>) async -> [CalendarEvent] {
        eventRequests.append((range, calendarIDs))
        let answer = storedEvents.filter {
            calendarIDs.contains($0.calendarIdentifier) && $0.end > range.start && $0.start < range.end
        }
        if !answerDelays.isEmpty {
            try? await Task.sleep(for: answerDelays.removeFirst())
        }
        return answer
    }

    func save(_ draft: EventDraft) async throws -> CalendarEvent {
        savedDrafts.append(draft)
        if let failure { throw failure }
        let id = draft.id ?? CalendarSourceID.qualified("new-\(savedDrafts.count)", in: self.id)
        let info = calendars.first { $0.id == draft.calendarIdentifier }
        let event = CalendarEvent.fake(
            id: id,
            title: draft.trimmedTitle,
            start: draft.start,
            end: draft.end,
            calendar: info?.id ?? draft.calendarIdentifier,
            source: self.id
        )
        storedEvents.removeAll { $0.id == id }
        storedEvents.append(event)
        return event
    }

    func delete(_ event: CalendarEvent) async throws {
        deletedEvents.append(event)
        if let failure { throw failure }
        storedEvents.removeAll { $0.id == event.id }
    }

    func pageURL(for event: CalendarEvent) -> URL? {
        URL(string: "https://calendar.example/\(id)/\(event.eventIdentifier)")
    }

    // MARK: CalendarPermission

    var wasRefused: Bool { refused }

    func requestAccess() async {
        accessRequests += 1
        refused = !grantsOnRequest
        status = grantsOnRequest ? .ready : .needsPermission
    }
}

extension CalendarInfo {
    static func fake(_ id: String, title: String? = nil, source: String, writable: Bool = true) -> CalendarInfo {
        CalendarInfo(
            id: id,
            title: title ?? id,
            sourceTitle: source,
            color: .blue,
            sourceID: source,
            isWritable: writable
        )
    }
}

extension CalendarEvent {
    static func fake(
        id: String? = nil,
        title: String,
        start: Date,
        end: Date,
        calendar: String,
        source: String,
        isAllDay: Bool = false
    ) -> CalendarEvent {
        CalendarEvent(
            id: id ?? "\(source)|\(title)",
            title: title,
            start: start,
            end: end,
            isAllDay: isAllDay,
            color: .blue,
            joinURL: nil,
            location: nil,
            notes: nil,
            url: nil,
            calendarTitle: calendar,
            calendarIdentifier: calendar,
            attendees: [],
            isEditable: true,
            eventIdentifier: id ?? "\(source)|\(title)",
            sourceID: source
        )
    }
}
