import SwiftUI

/// Layout of the calendar tab.
enum CalendarDisplayMode: String, CaseIterable, Identifiable {
    /// Seven day tiles on top, the selected day's events under them. The
    /// raw value predates the week strip (it was a month grid) and keeps
    /// the stored choice.
    case week = "gridAndList"
    /// The coming days as one rolling agenda.
    case listOnly
    /// Google-Calendar-style grid: day columns over 24 scrolling hours.
    case weekHours

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .week: "calendar"
        case .listOnly: "list.bullet"
        case .weekHours: "calendar.day.timeline.left"
        }
    }
}

/// A calendar from one calendar source, such as a system one (iCloud,
/// Exchange, …).
struct CalendarInfo: Identifiable, Equatable {
    /// Unique across sources (see `CalendarSourceID`).
    let id: String
    let title: String
    /// Account the calendar belongs to — "iCloud", "Google", …
    let sourceTitle: String
    let color: Color
    /// The `CalendarSource` that owns the calendar.
    var sourceID: String = CalendarSourceID.eventKit
    /// Accepts new and edited events.
    var isWritable: Bool = true
}

struct CalendarEvent: Identifiable, Equatable, Sendable {
    /// One invitee, mapped from `EKParticipant`. Rows are keyed by position
    /// — two attendees can legitimately share a name and lack an email.
    struct Attendee: Equatable, Sendable {
        enum Status: Equatable, Sendable {
            case accepted, declined, tentative, pending, unknown
        }

        let name: String
        let email: String?
        let status: Status
        let isOrganizer: Bool
        let isCurrentUser: Bool

        /// What the row shows: the name, or the address when there is none.
        var displayName: String { name.isEmpty ? (email ?? "?") : name }
    }

    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
    /// Meeting link extracted from the event's URL or notes, if any.
    let joinURL: URL?
    let location: String?
    let notes: String?
    /// The event's own URL field, untouched — `joinURL` may come from notes.
    let url: URL?
    let calendarTitle: String
    let calendarIdentifier: String
    let attendees: [Attendee]
    /// The calendar accepts changes and the event is ours — an invite from
    /// someone else can only be answered, not rewritten.
    let isEditable: Bool
    /// Unique across sources; what `EventDraft.id` carries for an edit.
    let eventIdentifier: String
    /// The `CalendarSource` that owns the event.
    var sourceID: String = CalendarSourceID.eventKit

    /// Midnight starting the last day the event covers: the day of
    /// (end − 1s), since an event ending exactly at midnight — which is how
    /// EventKit ends all-day events — must not spill onto the next day.
    func lastDay(in calendar: Calendar) -> Date {
        calendar.startOfDay(for: max(start, end - 1))
    }
}

/// Form values for a new or edited event. `id == nil` creates.
struct EventDraft: Equatable, Sendable {
    var id: String?
    var title = ""
    var calendarIdentifier: String
    var start: Date
    var end: Date
    var isAllDay = false
    var location = ""
    var notes = ""
    var url = ""

    /// A blank one-hour slot on `day`: the next full hour for today, 09:00
    /// for any other day.
    static func new(on day: Date, calendarIdentifier: String, calendar: Calendar) -> EventDraft {
        let dayStart = calendar.startOfDay(for: day)
        let start: Date
        if calendar.isDateInToday(day) {
            let now = Date()
            let hour = calendar.component(.hour, from: now)
            start = calendar.date(bySettingHour: min(hour + 1, 23), minute: 0, second: 0, of: now) ?? now
        } else {
            start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart) ?? dayStart
        }
        return EventDraft(
            calendarIdentifier: calendarIdentifier,
            start: start,
            end: start.addingTimeInterval(3600)
        )
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Title present and the range makes sense; an all-day event may start
    /// and end on the same day.
    var isValid: Bool {
        guard !trimmedTitle.isEmpty else { return false }
        return isAllDay ? end >= start : end > start
    }

    /// The dates to store. All-day spans whole days: midnight to the last
    /// second of the last day, which is how Calendar.app stores them.
    func storedRange(in calendar: Calendar) -> (start: Date, end: Date) {
        guard isAllDay else { return (start, end) }
        let last = calendar.startOfDay(for: max(start, end))
        return (
            calendar.startOfDay(for: start),
            calendar.date(byAdding: DateComponents(day: 1, second: -1), to: last) ?? last
        )
    }
}

extension String {
    /// The text without the blanks around it; nil when nothing is left.
    var nonBlank: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

extension EventDraft {
    /// Prefilled from an existing event. An all-day event's end is shown
    /// as its last day, not the midnight EventKit stores.
    init(event: CalendarEvent, calendar: Calendar) {
        self.init(
            id: event.eventIdentifier,
            title: event.title,
            calendarIdentifier: event.calendarIdentifier,
            start: event.start,
            end: event.isAllDay ? event.lastDay(in: calendar) : event.end,
            isAllDay: event.isAllDay,
            location: event.location ?? "",
            notes: event.notes ?? "",
            url: event.url?.absoluteString ?? ""
        )
    }
}
