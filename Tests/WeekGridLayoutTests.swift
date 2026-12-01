import XCTest

/// Where the week-by-hours grid puts events: the days it shows, timed
/// blocks by time with side-by-side columns for overlaps, the all-day
/// strip, events split across midnight, and the hour it opens at.
final class WeekGridLayoutTests: XCTestCase {
    /// Fixed so day boundaries never depend on the machine running the tests.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// `hour`:`minute` on `day` March 2026, UTC. 2 March 2026 is a Monday.
    private func march(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func event(_ title: String, from start: Date, to end: Date, allDay: Bool = false) -> CalendarEvent {
        .fake(id: title, title: title, start: start, end: end, calendar: "home", source: "test", isAllDay: allDay)
    }

    /// Tuesday 3 March, a day with no events seen at 18:00 on Friday 6 March.
    private func layout(_ events: [CalendarEvent], days: [Date]? = nil, now: Date? = nil) -> WeekGridLayout {
        WeekGridLayout(events: events, days: days ?? [march(3)], calendar: calendar, now: now ?? march(6, 18))
    }

    /// "title start–end column/count" for each block of `day`, in order of start.
    private func blocks(_ layout: WeekGridLayout, day index: Int = 0) -> [String] {
        let format = DateFormatter()
        format.timeZone = calendar.timeZone
        format.dateFormat = "d HH:mm"
        return layout.days[index].blocks.map {
            "\($0.event.title) \(format.string(from: $0.start))–\(format.string(from: $0.end)) \($0.column)/\($0.columnCount)"
        }
    }

    // MARK: Repeating events

    /// A repeating run shares one id across its occurrences: the week shows
    /// every occurrence, and drops only the same occurrence met on two days.
    func testEveryOccurrenceOfARepeatingEventIsKept() {
        let run = { (day: Int) in
            CalendarEvent.fake(id: "run", title: "Run", start: self.march(day, 9), end: self.march(day, 10), calendar: "home", source: "test")
        }
        let perDay = [[run(3)], [run(7)], [run(8)], [run(8)]]
        XCTAssertEqual(WeekGridLayout.uniqueEvents(perDay).map(\.start), [march(3, 9), march(7, 9), march(8, 9)])
    }

    // MARK: Timed blocks

    func testABlockIsPlacedByItsTimeOnItsDay() {
        let grid = layout(
            [
                event("Standup", from: march(3, 9, 30), to: march(3, 10)),
                event("Other day", from: march(4, 9), to: march(4, 10)),
            ],
            days: [march(3), march(4)]
        )

        XCTAssertEqual(grid.days.map(\.date), [march(3), march(4)])
        XCTAssertEqual(blocks(grid, day: 0), ["Standup 3 09:30–3 10:00 0/1"])
        XCTAssertEqual(blocks(grid, day: 1), ["Other day 4 09:00–4 10:00 0/1"])
    }

    func testOverlappingEventsShareTheWidthAndOthersTakeAllOfIt() {
        let grid = layout([
            event("Review", from: march(3, 10), to: march(3, 12)),
            event("Call", from: march(3, 11), to: march(3, 11, 30)),
            // Starts as Call ends, still inside Review: back in column 1.
            event("Sync", from: march(3, 11, 30), to: march(3, 12, 30)),
            // Starts as the group ends: on its own again.
            event("Lunch", from: march(3, 12, 30), to: march(3, 13, 30)),
        ])

        XCTAssertEqual(blocks(grid), [
            "Review 3 10:00–3 12:00 0/2",
            "Call 3 11:00–3 11:30 1/2",
            "Sync 3 11:30–3 12:30 1/2",
            "Lunch 3 12:30–3 13:30 0/1",
        ])
    }

    func testAnEventAcrossMidnightIsSplitIntoOneBlockPerDay() {
        let grid = layout(
            [
                event("Night shift", from: march(3, 22), to: march(5, 2)),
                // Ends exactly at midnight: nothing spills onto Wednesday.
                event("Late", from: march(3, 23), to: march(4)),
            ],
            days: [march(3), march(4), march(5)]
        )

        XCTAssertEqual(blocks(grid, day: 0), ["Night shift 3 22:00–4 00:00 0/2", "Late 3 23:00–4 00:00 1/2"])
        XCTAssertEqual(blocks(grid, day: 1), ["Night shift 4 00:00–5 00:00 0/1"])
        XCTAssertEqual(blocks(grid, day: 2), ["Night shift 5 00:00–5 02:00 0/1"])
    }

    // MARK: All-day strip

    func testAllDayEventsGoToTheStripOfEveryDayTheyCover() {
        let grid = layout(
            [
                // How EventKit stores a two-day all-day event: midnight to midnight.
                event("Conference", from: march(3), to: march(5), allDay: true),
                event("Standup", from: march(3, 9), to: march(3, 10)),
            ],
            days: [march(3), march(4), march(5)]
        )

        XCTAssertEqual(grid.days.map { $0.allDay.map(\.title) }, [["Conference"], ["Conference"], []])
        XCTAssertEqual(blocks(grid, day: 0), ["Standup 3 09:00–3 10:00 0/1"])
        XCTAssertEqual(blocks(grid, day: 1), [])
    }

    // MARK: Scroll hour

    func testTodayOpensAtTheCurrentHour() {
        let week = (2...8).map { march($0) }
        let grid = layout([event("Early", from: march(3, 7), to: march(3, 8))], days: week, now: march(5, 14, 40))

        XCTAssertEqual(grid.scrollHour, 14)
    }

    func testAnotherWeekOpensAtItsEarliestEvent() {
        let week = (2...8).map { march($0) }
        let grid = layout(
            [
                event("Planning", from: march(2, 11), to: march(2, 12)),
                event("Gym", from: march(4, 7, 30), to: march(4, 8, 30)),
                // All-day events sit in the strip and do not move the grid.
                event("Holiday", from: march(6), to: march(7), allDay: true),
            ],
            days: week,
            now: march(20, 15)
        )

        XCTAssertEqual(grid.scrollHour, 7)
    }

    func testAnEmptyDayOpensAtEight() {
        let grid = layout([event("Holiday", from: march(3), to: march(4), allDay: true)])

        XCTAssertEqual(grid.scrollHour, 8)
    }

    // MARK: Days

    func testTheWeekStartsOnMondayEvenWhenTheCalendarStartsOnSunday() {
        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1

        // Sunday 8 March belongs to the week of Monday 2 March.
        let days = WeekGridLayout.week(containing: march(8, 15), calendar: sundayFirst)

        XCTAssertEqual(days, (2...8).map { march($0) })
    }

    func testAWidePanelShowsTheWeekAndANarrowOneTheDay() {
        // The default panel is 340 points wide.
        XCTAssertEqual(WeekGridLayout.Columns(width: 340), .day)
        XCTAssertEqual(WeekGridLayout.Columns(width: 620), .week)
        XCTAssertEqual(WeekGridLayout.shownDays(around: march(4, 15), columns: .week, calendar: calendar), (2...8).map { march($0) })
        XCTAssertEqual(WeekGridLayout.shownDays(around: march(4, 15), columns: .day, calendar: calendar), [march(4)])
    }

    func testOneStepIsAWeekInWeekModeAndADayInDayMode() {
        XCTAssertEqual(WeekGridLayout.step(from: march(4), by: 1, columns: .week, calendar: calendar), march(11))
        XCTAssertEqual(WeekGridLayout.step(from: march(4), by: -1, columns: .day, calendar: calendar), march(3))
    }
}
