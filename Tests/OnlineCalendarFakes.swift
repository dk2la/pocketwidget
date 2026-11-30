import Foundation

/// A scripted provider calendar API: answers with the calendars and events
/// it holds, fails on demand like a provider would, and records every
/// request. Calls arrive from child tasks, hence the lock.
final class FakeOnlineCalendarClient: OnlineCalendarClient, @unchecked Sendable {
    struct Request: Equatable {
        enum Kind: Equatable { case calendars, events, create, update, delete }
        let kind: Kind
        var calendarID: String?
        var eventID: String?
        var draft: RemoteEventDraft?
    }

    private let lock = NSLock()
    private var _calendars: [RemoteCalendar]
    private var _events: [RemoteEvent]
    private var _failure: OnlineCalendarError?
    private var _requests: [Request] = []

    init(calendars: [RemoteCalendar] = [], events: [RemoteEvent] = []) {
        _calendars = calendars
        _events = events
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var remoteCalendars: [RemoteCalendar] {
        get { locked { _calendars } }
        set { locked { _calendars = newValue } }
    }

    var remoteEvents: [RemoteEvent] {
        get { locked { _events } }
        set { locked { _events = newValue } }
    }

    /// Thrown by every next request until cleared.
    var failure: OnlineCalendarError? {
        get { locked { _failure } }
        set { locked { _failure = newValue } }
    }

    var requests: [Request] { locked { _requests } }

    func requests(_ kind: Request.Kind) -> [Request] { requests.filter { $0.kind == kind } }

    func resetRequests() { locked { _requests = [] } }

    private func record(_ request: Request) throws {
        let failure = locked {
            _requests.append(request)
            return _failure
        }
        if let failure { throw failure }
    }

    func calendars() async throws -> [RemoteCalendar] {
        try record(Request(kind: .calendars))
        return remoteCalendars
    }

    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent] {
        try record(Request(kind: .events, calendarID: calendarID))
        return remoteEvents.filter { $0.calendarID == calendarID && $0.end > range.start && $0.start < range.end }
    }

    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent {
        try record(Request(kind: .create, calendarID: calendarID, draft: draft))
        let event = RemoteEvent.fake(id: "new-\(requests.count)", calendar: calendarID, title: draft.title, start: draft.start, end: draft.end)
        locked { _events.append(event) }
        return event
    }

    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent {
        try record(Request(kind: .update, calendarID: calendarID, eventID: eventID, draft: draft))
        let event = RemoteEvent.fake(id: eventID, calendar: calendarID, title: draft.title, start: draft.start, end: draft.end)
        locked {
            _events.removeAll { $0.id == eventID }
            _events.append(event)
        }
        return event
    }

    func delete(eventID: String, calendarID: String) async throws {
        try record(Request(kind: .delete, calendarID: calendarID, eventID: eventID))
        locked { _events.removeAll { $0.id == eventID && $0.calendarID == calendarID } }
    }
}

extension RemoteCalendar {
    static func fake(
        _ id: String, title: String? = nil, color: String? = "#FF0000", writable: Bool = true, primary: Bool = false
    ) -> RemoteCalendar {
        RemoteCalendar(id: id, title: title ?? id, colorHex: color, isWritable: writable, isPrimary: primary)
    }
}

extension RemoteEvent {
    static func fake(
        id: String,
        calendar: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        isOwn: Bool = true,
        pageURL: URL? = nil
    ) -> RemoteEvent {
        RemoteEvent(
            id: id,
            calendarID: calendar,
            title: title,
            start: start,
            end: end,
            isAllDay: isAllDay,
            location: nil,
            notes: nil,
            url: nil,
            joinURL: nil,
            attendees: [],
            isOwn: isOwn,
            pageURL: pageURL
        )
    }
}
