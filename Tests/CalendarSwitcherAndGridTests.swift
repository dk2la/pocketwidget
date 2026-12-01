import XCTest

/// What the source switcher and the week grid add to the Calendar module:
/// the module-only source filter ("All calendars" or one account, combined
/// with the visibility choice, remembered, never applied to readers outside
/// the module), and a new event from an empty slot of the grid.
@MainActor
final class CalendarSwitcherAndGridTests: XCTestCase {
    private var defaults: UserDefaults!
    private var system: FakeCalendarSource!
    private var other: FakeCalendarSource!

    /// Fixed so day boundaries never depend on the machine running the tests.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()
    /// Tuesday 10 March 2026, noon UTC.
    private let now = Date(timeIntervalSince1970: 1_773_144_000)
    private static let work = CalendarSourceID.qualified("work", in: "acc1")

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "CalendarSwitcherAndGridTests-\(UUID().uuidString)")
        // Two accounts on the Mac, iCloud (Home, Family) and a Google one,
        // plus a connected other account.
        system = FakeCalendarSource(
            id: CalendarSourceID.eventKit,
            calendars: [
                Self.systemCalendar("home", account: "iCloud"),
                Self.systemCalendar("family", account: "iCloud"),
                Self.systemCalendar("team", account: "anna@gmail.com"),
            ],
            events: [
                event("Dentist", hour: 15, calendar: "home", source: CalendarSourceID.eventKit),
                event("Dinner", hour: 19, calendar: "family", source: CalendarSourceID.eventKit),
                event("Review", hour: 11, calendar: "team", source: CalendarSourceID.eventKit),
            ]
        )
        other = FakeCalendarSource(
            id: "acc1",
            calendars: [
                CalendarInfo(id: Self.work, title: "Work", sourceTitle: "anna@work.com", color: .blue, sourceID: "acc1"),
            ],
            events: [event("Standup", hour: 9, calendar: Self.work, source: "acc1")]
        )
    }

    private static func systemCalendar(_ id: String, account: String) -> CalendarInfo {
        CalendarInfo(id: id, title: id.capitalized, sourceTitle: account, color: .blue)
    }

    private func event(_ title: String, hour: Int, calendar id: String, source: String) -> CalendarEvent {
        .fake(
            id: "\(source)-\(title)", title: title,
            start: march(10, hour), end: march(10, hour + 1), calendar: id, source: source
        )
    }

    private func march(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func makeService(_ sources: [FakeCalendarSource]? = nil) async -> CalendarService {
        let service = CalendarService(
            sources: sources ?? [system, other],
            permission: system,
            defaults: defaults,
            calendar: calendar,
            now: { [now] in now }
        )
        await service.settle()
        await service.refresh()
        return service
    }

    /// What the module's views show on 10 March.
    private func shown(_ service: CalendarService) -> [String] {
        service.shownEvents(forDay: march(10)).map(\.title)
    }

    /// What the assistant reads on 10 March.
    private func unfiltered(_ service: CalendarService) -> [String] {
        service.events(forDay: march(10)).map(\.title)
    }

    // MARK: Source switcher

    func testAllCalendarsShowsEveryAccount() async {
        let service = await makeService()

        XCTAssertEqual(service.sourceFilter, .all)
        XCTAssertEqual(shown(service), ["Standup", "Review", "Dentist", "Dinner"])
    }

    func testTheAccountsAreListedByTitle() async {
        let service = await makeService()

        XCTAssertEqual(service.sourceAccounts.map(\.title), ["anna@gmail.com", "anna@work.com", "iCloud"])
    }

    func testOneAccountShowsOnlyItsEventsInTheModule() async {
        let service = await makeService()

        service.setSourceFilter(.account("iCloud"))
        XCTAssertEqual(shown(service), ["Dentist", "Dinner"])

        service.setSourceFilter(.account("anna@work.com"))
        XCTAssertEqual(shown(service), ["Standup"])
    }

    func testReadersOutsideTheModuleSeeEveryEnabledCalendar() async {
        let service = await makeService()
        service.toggleCalendar("family")
        await service.settle()

        service.setSourceFilter(.account("anna@work.com"))

        XCTAssertEqual(unfiltered(service), ["Standup", "Review", "Dentist"])
    }

    func testHiddenCalendarsOfTheChosenAccountStayHidden() async {
        let service = await makeService()
        service.setSourceFilter(.account("iCloud"))

        service.toggleCalendar("family")
        await service.settle()

        XCTAssertEqual(shown(service), ["Dentist"])
    }

    func testTheChoiceSurvivesARestart() async {
        let first = await makeService()
        first.setSourceFilter(.account("anna@gmail.com"))

        let reopened = await makeService()

        XCTAssertEqual(reopened.sourceFilter, .account("anna@gmail.com"))
        XCTAssertEqual(shown(reopened), ["Review"])
    }

    func testAnAccountThatIsGoneFallsBackToAllCalendars() async {
        let first = await makeService()
        first.setSourceFilter(.account("anna@work.com"))

        let reopened = await makeService([system])

        XCTAssertEqual(reopened.sourceFilter, .all)
        XCTAssertEqual(shown(reopened), ["Review", "Dentist", "Dinner"])
    }

    func testRemovingTheChosenAccountFallsBackToAllCalendars() async {
        let service = await makeService()
        service.setSourceFilter(.account("anna@work.com"))

        service.removeSource(id: "acc1")
        await service.settle()

        XCTAssertEqual(service.sourceFilter, .all)
        XCTAssertEqual(shown(service), ["Review", "Dentist", "Dinner"])
    }

    func testDemoModeFiltersTheDemoCalendarsAndKeepsTheRealChoice() async {
        let service = await makeService()
        service.setSourceFilter(.account("anna@work.com"))
        let demoCalendars = [
            CalendarInfo(id: "demo.work", title: "Work", sourceTitle: "Work", color: .blue, sourceID: CalendarSourceID.demo),
            CalendarInfo(id: "demo.home", title: "Home", sourceTitle: "Personal", color: .green, sourceID: CalendarSourceID.demo),
        ]
        let demoEvents = [
            event("Pitch", hour: 11, calendar: "demo.work", source: CalendarSourceID.demo),
            event("Yoga", hour: 18, calendar: "demo.home", source: CalendarSourceID.demo),
        ]

        service.enterDemo(calendars: demoCalendars, events: demoEvents)
        await service.settle()
        XCTAssertEqual(service.sourceFilter, .all)
        XCTAssertEqual(service.sourceAccounts.map(\.title), ["Personal", "Work"])
        service.setSourceFilter(.account("Personal"))
        XCTAssertEqual(shown(service), ["Yoga"])
        XCTAssertEqual(unfiltered(service), ["Pitch", "Yoga"])

        service.exitDemo()
        await service.settle()
        XCTAssertEqual(service.sourceFilter, .account("anna@work.com"))
        XCTAssertEqual(shown(service), ["Standup"])
    }

    /// "Done, calendar added" must show the new account's events, so the
    /// switcher goes back to "All calendars" and keeps it.
    func testACalendarAddedInAnotherAccountSwitchesToAllCalendars() async {
        let service = await makeService()
        service.setSourceFilter(.account("iCloud"))
        service.openAddCalendar()

        system.scriptedCalendars.append(Self.systemCalendar("outlook", account: "anna@outlook.com"))
        system.storedEvents.append(event("Yoga", hour: 7, calendar: "outlook", source: CalendarSourceID.eventKit))
        system.storeChanged()
        await service.settle()

        XCTAssertTrue(service.calendarWasAdded)
        XCTAssertEqual(service.sourceFilter, .all)
        XCTAssertTrue(shown(service).contains("Yoga"))
        let reopened = await makeService()
        XCTAssertEqual(reopened.sourceFilter, .all)
    }

    // MARK: Creating from the week grid

    func testAnEmptySlotOpensTheFormAtThatHourForOneHour() async {
        let service = await makeService()

        service.startCreating(at: march(12, 14))

        XCTAssertTrue(service.isCreating)
        let draft = service.newDraft()
        XCTAssertEqual(draft.start, march(12, 14))
        XCTAssertEqual(draft.end, march(12, 15))
        XCTAssertFalse(draft.isAllDay)
    }

    func testTheButtonAfterASlotOpensTheUsualBlankForm() async {
        let service = await makeService()
        service.startCreating(at: march(12, 14))
        service.cancelCreating()

        service.startCreating(on: march(13))

        XCTAssertEqual(service.newDraft().start, march(13, 9))
    }

    func testAnEventSavedFromASlotShowsInTheGrid() async throws {
        let service = await makeService()
        service.startCreating(at: march(12, 14))
        var draft = service.newDraft()
        draft.title = "Interview"
        draft.calendarIdentifier = "home"

        try await service.save(draft: draft)

        XCTAssertEqual(service.shownEvents(forDay: march(12)).map(\.title), ["Interview"])
        XCTAssertEqual(service.shownEvents(forDay: march(12)).first?.start, march(12, 14))
    }
}
