import Foundation

/// Where the week-by-hours grid puts events. Pure: no SwiftUI, no clock.
struct WeekGridLayout: Equatable {
    /// A timed event's piece on one day, clamped to that day.
    struct Block: Equatable, Identifiable {
        let event: CalendarEvent
        let start: Date
        let end: Date
        /// Position among the overlapping blocks around it, from 0.
        var column = 0
        /// How many columns its group of overlapping blocks shares the
        /// day's width in; 1 takes all of it.
        var columnCount = 1
        var id: String { event.id }

        /// Where the block ends on screen: a short event still gets
        /// `minimumDuration`, so its neighbours leave it room.
        var shownEnd: Date { max(end, start.addingTimeInterval(WeekGridLayout.minimumDuration)) }
    }

    /// The shortest a block is drawn and collides; zero-length events stay
    /// readable.
    static let minimumDuration: TimeInterval = 20 * 60

    /// One column of the grid.
    struct Day: Equatable, Identifiable {
        /// Midnight starting the day.
        let date: Date
        /// All-day events covering the day, for the strip above the hours.
        let allDay: [CalendarEvent]
        /// Timed events, sorted by start, with their overlap columns.
        let blocks: [Block]
        var id: Date { date }
    }

    let days: [Day]
    /// The hour (0–23) the grid opens scrolled to: the current hour when
    /// today is shown, else the earliest timed event's hour, else 08:00.
    let scrollHour: Int

    /// - Parameters:
    ///   - events: the loaded events; ones off the shown days are ignored.
    ///   - days: the shown days in order, any time within each.
    ///   - now: decides which day is today and its hour.
    init(events: [CalendarEvent], days: [Date], calendar: Calendar, now: Date) {
        let days = days.map { date in
            let dayStart = calendar.startOfDay(for: date)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            // An event ending exactly at midnight stays off the next day; a
            // zero-length one still shows on its own day.
            let onDay = events.filter { event in
                event.start < dayEnd && (event.end > dayStart || event.start >= dayStart)
            }
            let allDay = onDay.filter(\.isAllDay).sorted { ($0.start, $0.title) < ($1.start, $1.title) }
            let blocks = onDay
                .filter { !$0.isAllDay }
                .map { Block(event: $0, start: max($0.start, dayStart), end: min($0.end, dayEnd)) }
            return Day(date: dayStart, allDay: allDay, blocks: Self.columned(blocks))
        }
        self.days = days
        if days.contains(where: { calendar.isDate($0.date, inSameDayAs: now) }) {
            scrollHour = calendar.component(.hour, from: now)
        } else if let earliest = days.flatMap(\.blocks).map({ calendar.component(.hour, from: $0.start) }).min() {
            scrollHour = earliest
        } else {
            scrollHour = 8
        }
    }

    /// Sorts blocks by start (longer first on a tie) and gives each group
    /// of transitively overlapping blocks side-by-side columns: a block
    /// takes the first column that is free by its start.
    private static func columned(_ blocks: [Block]) -> [Block] {
        let sorted = blocks.sorted { ($0.start, $1.shownEnd) < ($1.start, $0.shownEnd) }
        var placed: [Block] = []
        var group: [Block] = []
        var columnEnds: [Date] = []
        var groupEnd = Date.distantPast

        func closeGroup() {
            placed += group.map { block in
                var block = block
                block.columnCount = columnEnds.count
                return block
            }
            group = []
            columnEnds = []
        }

        for var block in sorted {
            if block.start >= groupEnd { closeGroup() }
            if let free = columnEnds.firstIndex(where: { $0 <= block.start }) {
                block.column = free
                columnEnds[free] = block.shownEnd
            } else {
                block.column = columnEnds.count
                columnEnds.append(block.shownEnd)
            }
            groupEnd = max(groupEnd, block.shownEnd)
            group.append(block)
        }
        closeGroup()
        return placed
    }

    /// How many day columns the grid shows; also the size of one step.
    enum Columns: Equatable {
        /// Seven days, Monday first; a step moves a week.
        case week
        /// One day; a step moves a day.
        case day

        /// Seven hour columns are unreadable in a narrow panel.
        init(width: CGFloat) {
            self = width >= Self.weekMinimumWidth ? .week : .day
        }

        /// Content width from which the whole week fits.
        static let weekMinimumWidth: CGFloat = 480
    }

    /// The days shown around `anchor`: its week, or the day itself.
    static func shownDays(around anchor: Date, columns: Columns, calendar: Calendar) -> [Date] {
        switch columns {
        case .week: week(containing: anchor, calendar: calendar)
        case .day: [calendar.startOfDay(for: anchor)]
        }
    }

    /// The shown days' events, each once: an event spanning several days
    /// appears in each day's list. Keyed by id and start, since every
    /// occurrence of a repeating event shares one id.
    static func uniqueEvents(_ perDay: [[CalendarEvent]]) -> [CalendarEvent] {
        var seen = Set<String>()
        return perDay.joined().filter { seen.insert("\($0.id)|\($0.start.timeIntervalSince1970)").inserted }
    }

    /// `anchor` moved by `steps` weeks or days.
    static func step(from anchor: Date, by steps: Int, columns: Columns, calendar: Calendar) -> Date {
        let days = columns == .week ? 7 * steps : steps
        return calendar.date(byAdding: .day, value: days, to: anchor) ?? anchor
    }

    /// The seven days, Monday first, of the week holding `day` — whatever
    /// the calendar's own first weekday, like the rest of Pocket.
    static func week(containing day: Date, calendar: Calendar) -> [Date] {
        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        guard let week = mondayFirst.dateInterval(of: .weekOfYear, for: day) else { return [] }
        return (0..<7).compactMap { mondayFirst.date(byAdding: .day, value: $0, to: week.start) }
    }
}
