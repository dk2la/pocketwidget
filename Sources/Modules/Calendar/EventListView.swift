import AppKit
import SwiftUI

/// The week of the selected day: a strip of seven day tiles, then that
/// day's events as one grouped card with start and end stacked, closed by
/// a "New event at 17:00" row. The next joinable event gets an accent
/// countdown in plain words ("in 12 min", "now") and a Join button when it
/// has a meeting link.
struct WeekView: View {
    var service: CalendarService
    let now: Date

    private var calendar: Calendar { service.calendar }

    var body: some View {
        let day = service.selectedDay
        let count = service.shownEvents(forDay: day).count
        if count == 0 {
            // The week strip and the day's title stay — an empty day
            // must still let the user move to another one.
            VStack(alignment: .leading, spacing: 14) {
                week
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: sectionTitle)
                        .padding(.top, 6)
                    ModuleEmptyScreen(label: L10n.t(.calNoEvents))
                }
                if canCreate {
                    EmptyActionBar(label: newEventLabel) { service.startCreating(on: day) }
                        .padding(.top, -4)
                }
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    week
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: sectionTitle, trailing: "\(count)")
                            .padding(.top, 6)
                        EventGroup(
                            service: service,
                            day: day,
                            now: now,
                            stacked: true,
                            addRow: canCreate
                                ? AddRow(label: newEventLabel, iconSlot: 42) { service.startCreating(on: day) }
                                : nil
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var week: some View {
        CalendarRangeBar(service: service, columns: .week)
        HStack(spacing: 6) {
            ForEach(WeekGridLayout.week(containing: service.selectedDay, calendar: calendar), id: \.self, content: dayTile)
        }
    }

    /// "Today · Tue 27 Oct", or just the date further out.
    private var sectionTitle: String {
        let date = CalendarService.dayFormatter.string(from: service.selectedDay)
        let label = service.dayLabel(service.selectedDay)
        return label == date ? date : "\(label) · \(date)"
    }

    /// Weekday, number, up to three event dots. The selected day is the
    /// light tile; today keeps an accent numeral when another day is picked.
    private func dayTile(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: service.selectedDay)
        let isPast = day < calendar.startOfDay(for: now)
        let count = service.shownEvents(forDay: day).count
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        let numeral: Color = isSelected ? Theme.inkOnAccent
            : calendar.isDateInToday(day) ? Theme.accent
            : isPast ? Theme.textTertiary
            : Theme.textPrimary
        return Button {
            service.select(day: day)
        } label: {
            VStack(spacing: 4) {
                Text(CalendarService.weekdayFormatter.string(from: day))
                    .font(Theme.captionFont)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? Theme.inkOnAccent.opacity(0.65) : Theme.textTertiary)
                Text("\(calendar.component(.day, from: day))")
                    .font(Theme.titleFont)
                    .monospacedDigit()
                    .foregroundStyle(numeral)
                HStack(spacing: 3) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in
                        StatusDot(
                            color: isSelected ? Theme.inkOnAccent : isPast ? Theme.textQuaternary : Theme.textSecondary,
                            size: 4
                        )
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(shape.fill(isSelected ? Theme.lightFill : Theme.cardFill))
            .overlay(shape.stroke(Theme.hairlineSoft, lineWidth: isSelected ? 0 : 1))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
    }

    private var canCreate: Bool { !service.writableCalendars.isEmpty }

    /// Names the slot the new event will take — the same one the form opens
    /// with (next full hour today, 09:00 otherwise).
    private var newEventLabel: String {
        let draft = EventDraft.new(on: service.selectedDay, calendarIdentifier: "", calendar: calendar)
        return L10n.f(.calNewEventAt, EventRow.time(draft.start))
    }
}

/// "26 Oct – 1 Nov", or one day, between the arrows that move by that much;
/// the title jumps back to today.
struct CalendarRangeBar: View {
    var service: CalendarService
    let columns: WeekGridLayout.Columns
    var showsHelp = false

    var body: some View {
        HStack(spacing: 2) {
            Button {
                service.goToToday()
            } label: {
                Text(title)
                    .font(Theme.bodyFont)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help(help(.weekGridBackToToday))
            Spacer(minLength: 0)
            HeaderIconButton("chevron.left", help: help(columns == .week ? .weekGridPreviousWeek : .weekGridPreviousDay)) {
                service.step(-1, columns: columns)
            }
            HeaderIconButton("chevron.right", help: help(columns == .week ? .weekGridNextWeek : .weekGridNextDay)) {
                service.step(1, columns: columns)
            }
        }
        .padding(.leading, 4)
    }

    private var title: String {
        let days = WeekGridLayout.shownDays(around: service.selectedDay, columns: columns, calendar: service.calendar)
        let format = columns == .week ? CalendarService.dateFormatter : CalendarService.dayFormatter
        return [days.first, days.dropFirst().last]
            .compactMap(\.self)
            .map(format.string(from:))
            .joined(separator: " – ")
    }

    private func help(_ key: CalendarKey) -> String {
        showsHelp ? L10n.t(key) : ""
    }
}

/// The coming week as one rolling list: the next meeting as a hero card,
/// then TODAY / TOMORROW / FRI 4 SEP sections. Answers "when is my next
/// meeting" the moment the tab opens.
struct AgendaListView: View {
    var service: CalendarService
    let now: Date

    var body: some View {
        let today = service.calendar.startOfDay(for: now)
        let days = (0..<8)
            .compactMap { service.calendar.date(byAdding: .day, value: $0, to: today) }
            .filter { !service.shownEvents(forDay: $0).isEmpty }
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if let upNext = service.shownEvents(forDay: today).first(where: { !$0.isAllDay && $0.end > now }) {
                    UpNextCard(event: upNext, now: now) {
                        service.open(upNext)
                    }
                }
                ForEach(days, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: service.dayLabel(day), trailing: "\(service.shownEvents(forDay: day).count)")
                        EventGroup(service: service, day: day, now: now)
                    }
                }
            }
        }
        .emptyScreen(when: days.isEmpty) {
            ModuleEmptyScreen(label: L10n.t(.calNoEvents))
        }
    }
}

/// The rest of today's first timed event that has not ended: when, where,
/// who, how long until — and Join right on the card.
private struct UpNextCard: View {
    let event: CalendarEvent
    let now: Date
    let onOpen: () -> Void

    private var guests: [String] {
        event.attendees.filter { !$0.isCurrentUser }.map(\.displayName)
    }

    var body: some View {
        Button(action: onOpen) {
            HeroCard {
                HStack(spacing: 7) {
                    StatusDot()
                    Text(L10n.t(.calUpNext))
                        .heroCaption()
                    Spacer(minLength: 0)
                    Text("\(EventRow.time(event.start)) – \(EventRow.time(event.end))")
                        .font(Theme.subFont)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                }
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title)
                            .font(Theme.heroFont)
                            .lineLimit(2)
                            .foregroundStyle(Theme.textPrimary)
                        if let place {
                            Text(place)
                                .font(Theme.subFont)
                                .lineLimit(1)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    CountdownText(text: EventRow.countdown(to: event, at: now))
                }
                if !guests.isEmpty || event.joinURL != nil {
                    HStack(spacing: 10) {
                        if !guests.isEmpty {
                            AvatarStack(names: guests)
                        }
                        Spacer(minLength: 0)
                        if let url = event.joinURL {
                            ModuleButton(label: L10n.t(.calJoin), systemName: "video.fill", kind: .accent, height: 34) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
        }
        .buttonStyle(PressableStyle())
    }

    /// The location, else the calendar it lives in.
    private var place: String? { event.location ?? event.calendarTitle.nonBlank }
}

/// One day's events in a single grouped card, closed by `addRow`.
private struct EventGroup: View {
    var service: CalendarService
    let day: Date
    let now: Date
    var stacked = false
    var addRow: AddRow?

    var body: some View {
        let events = service.shownEvents(forDay: day)
        // The row worth highlighting: upcoming-or-ongoing and close (≤2h).
        let next = service.calendar.isDateInToday(day)
            ? events.first { !$0.isAllDay && $0.end > now && $0.start.timeIntervalSince(now) <= 2 * 3600 }
            : nil
        GroupedCard {
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                EventRow(
                    event: event,
                    isNext: event.id == next?.id,
                    isLast: index == events.count - 1 && addRow == nil,
                    stacked: stacked,
                    now: now
                ) {
                    service.open(event)
                }
            }
            addRow
        }
    }
}

/// One event row of a grouped card. Clicking the row opens the detail; the
/// Join button on the next meeting joins it directly.
struct EventRow: View {
    let event: CalendarEvent
    let isNext: Bool
    let isLast: Bool
    /// The week view's layout: start over end in the time column, no
    /// colour bar, place under the title.
    let stacked: Bool
    let now: Date
    let onOpen: () -> Void

    /// "in 12 min", "in 1h 05m" or "now".
    static func countdown(to event: CalendarEvent, at now: Date) -> String {
        if event.start <= now { return L10n.t(.calNow) }
        let minutes = max(0, Int(event.start.timeIntervalSince(now) / 60))
        if minutes < 60 { return L10n.f(.calStartsInMinutes, minutes) }
        return L10n.f(.calStartsInHours, minutes / 60, minutes % 60)
    }

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    private var isPast: Bool { event.end <= now }

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.isAllDay ? "—" : Self.time(event.start))
                        .font(Theme.bodyFont)
                        .fontWeight(isNext ? .medium : .regular)
                        .foregroundStyle(isPast ? Theme.textQuaternary : isNext ? Theme.textPrimary : Theme.textSecondary)
                    if stacked, !event.isAllDay {
                        Text(Self.time(event.end))
                            .font(Theme.bodyFont)
                            .foregroundStyle(isPast ? Theme.textQuaternary : Theme.textTertiary)
                    }
                }
                .monospacedDigit()
                .frame(width: 42, alignment: .leading)
                if !stacked {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(event.color.opacity(isPast ? 0.45 : 1))
                        .frame(width: 3, height: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(Theme.bodyFont)
                        .fontWeight(isNext ? .semibold : .medium)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(isPast ? Theme.textTertiary : Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.subFont)
                        .lineLimit(1)
                        .foregroundStyle(isNext ? Theme.accent : Theme.textTertiary)
                }
                Spacer(minLength: 0)
                if isNext, let url = event.joinURL {
                    ModuleButton(label: L10n.t(.calJoin), kind: .accent, height: 26) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .groupedRow(isLast: isLast)
        }
        .buttonStyle(PressableStyle())
    }

    /// The countdown for the highlighted row, "All day", else
    /// "30m · Room 4".
    private var subtitle: String {
        if isNext { return Self.countdown(to: event, at: now) }
        if event.isAllDay { return L10n.t(.calAllDay) }
        if stacked { return event.location ?? event.calendarTitle }
        let minutes = Int(event.end.timeIntervalSince(event.start) / 60)
        let duration = minutes >= 60 ? String(format: "%dh%02d", minutes / 60, minutes % 60) : "\(minutes)m"
        return event.location.map { "\(duration) · \($0)" } ?? duration
    }

    private static let timeFormatter = DateFormatter(format: "HH:mm")
}
