import XCTest

/// The Calendar module's behaviour over scripted calendar sources: merging
/// the system calendars with online accounts, the visibility choice, where
/// a save goes, and demo mode.
@MainActor
final class CalendarServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var system: FakeCalendarSource!
    private var online: FakeCalendarSource!

    /// Fixed so day boundaries never depend on the machine running the tests.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()
    /// Tuesday 10 March 2026, noon UTC.
    private let now = Date(timeIntervalSince1970: 1_773_144_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "CalendarServiceTests-\(UUID().uuidString)")
        system = FakeCalendarSource(
            id: CalendarSourceID.eventKit,
            calendars: [.fake("home", title: "Home", source: CalendarSourceID.eventKit)]
        )
        online = FakeCalendarSource(
            id: "acc1",
            calendars: [.fake(Self.work, title: "Work", source: "acc1")]
        )
    }

    private static let work = CalendarSourceID.qualified("work", in: "acc1")

    private func makeService(_ sources: [FakeCalendarSource]? = nil) async -> CalendarService {
        let service = CalendarService(
            sources: sources ?? [system, online],
            permission: system,
            defaults: defaults,
            calendar: calendar,
            now: { [now] in now }
        )
        await service.settle()
        await service.refresh()
        return service
    }

    /// `hour` o'clock on `day` March 2026, UTC.
    private func march(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func event(
        _ title: String, day: Int, hour: Int, hours: Int = 1, calendar: String, source: String, id: String? = nil
    ) -> CalendarEvent {
        .fake(
            id: id ?? "\(source)-\(title)-\(day)-\(hour)",
            title: title,
            start: march(day, hour),
            end: march(day, hour + hours),
            calendar: calendar,
            source: source
        )
    }

    private func titles(on day: Int, in service: CalendarService) -> [String] {
        service.events(forDay: march(day)).map(\.title)
    }

    // MARK: Merging

    func testEventsFromSeveralSourcesAreMergedAndGroupedByDay() async {
        system.storedEvents = [
            event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id),
            event("Gym", day: 11, hour: 8, calendar: "home", source: system.id),
        ]
        online.storedEvents = [
            event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id),
        ]
        let service = await makeService()

        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup", "Dentist"])
        XCTAssertEqual(titles(on: 11, in: service), ["Gym"])
        XCTAssertEqual(Set(service.calendars.map(\.id)), ["home", Self.work])
    }

    func testTheSameMeetingInTwoSourcesIsShownOnce() async {
        system.storedEvents = [event("Planning", day: 10, hour: 14, calendar: "home", source: system.id)]
        online.storedEvents = [
            event("Planning", day: 10, hour: 14, calendar: Self.work, source: online.id),
            // Same title, another end: a different meeting.
            event("Planning", day: 10, hour: 14, hours: 2, calendar: Self.work, source: online.id, id: "long"),
        ]
        let service = await makeService()

        let planning = service.events(forDay: march(10))
        XCTAssertEqual(planning.count, 2)
        XCTAssertEqual(planning.first?.sourceID, system.id)
    }

    func testASlowAnswerForAMonthLeftBehindIsDropped() async {
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService()
        online.resetCounts()
        online.answerDelays = [.milliseconds(300)]
        let slow = Task { await service.refresh() }
        while online.eventRequests.isEmpty { await Task.yield() }

        online.storedEvents = []
        service.step(months: 1)
        await service.settle()
        await slow.value

        XCTAssertEqual(calendar.component(.month, from: service.displayedMonth), 4)
        XCTAssertTrue(service.eventsByDay.isEmpty)
    }

    func testAnAccountThatNeedsSignInAgainKeepsShowingItsEvents() async {
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService()
        online.status = .needsSignInAgain
        await service.settle()
        await service.refresh()

        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
        XCTAssertEqual(service.status(ofSource: online.id), .needsSignInAgain)
        XCTAssertFalse(service.writableCalendars.contains { $0.id == Self.work })
    }

    func testAWeekAcrossTwoMonthsShowsAllItsEvents() async {
        // Monday 30 March to Sunday 5 April 2026.
        let april5 = calendar.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 10))!
        system.storedEvents = [
            event("Planning", day: 30, hour: 9, calendar: "home", source: system.id),
            .fake(id: "brunch", title: "Brunch", start: april5, end: april5 + 3600, calendar: "home", source: system.id),
        ]
        let service = await makeService()

        for day in [march(31), april5] {
            service.select(day: day)
            await service.settle()

            let week = WeekGridLayout.week(containing: day, calendar: calendar)
            let shown = week.flatMap { service.events(forDay: $0).map(\.title) }
            XCTAssertEqual(shown, ["Planning", "Brunch"])
            let asked = system.eventRequests.last?.range
            XCTAssertLessThanOrEqual(asked?.start ?? .distantFuture, week[0])
            XCTAssertGreaterThanOrEqual(asked?.end ?? .distantPast, week[6] + 86400)
        }
    }

    func testTheDisplayModeIsRememberedAndOlderStoredModesStillRead() async {
        let first = await makeService()
        first.setDisplayMode(.weekHours)
        let reopened = await makeService()
        XCTAssertEqual(reopened.displayMode, .weekHours)

        // The week strip's value from before the grid existed.
        defaults.set("gridAndList", forKey: "calendar.displayMode")
        let older = await makeService()
        XCTAssertEqual(older.displayMode, .week)
    }

    // MARK: Access

    func testAccessIsGrantedWhenOnlyAnOnlineAccountIsReady() async {
        system.status = .needsPermission
        system.refused = true
        let service = await makeService()

        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(service.calendars.map(\.id), [Self.work])
    }

    func testAccessIsDeniedWhenThePermissionWasRefusedAndThereIsNoAccount() async {
        system.status = .needsPermission
        system.refused = true
        let service = await makeService([system])

        XCTAssertEqual(service.access, .denied)
    }

    /// Offline on a plane, or access revoked: the account's last events
    /// stay on screen rather than the module falling back to the empty
    /// screen.
    func testAnAccountThatIsUnreachableOrSignedOutKeepsTheModuleOpen() async {
        system.status = .needsPermission
        system.refused = true
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService()

        for status in [CalendarSourceStatus.unreachable, .needsSignInAgain] {
            online.status = status
            online.onChange?()
            await service.settle()

            XCTAssertEqual(service.access, .granted, "\(status)")
            XCTAssertEqual(titles(on: 10, in: service), ["Standup"], "\(status)")
        }
    }

    func testAccessIsUnknownUntilThePermissionIsAnswered() async {
        system.status = .needsPermission
        let service = await makeService([system])
        XCTAssertEqual(service.access, .unknown)

        await service.requestAccess()

        XCTAssertEqual(system.accessRequests, 1)
        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(service.calendars.map(\.id), ["home"])
    }

    // MARK: Visibility

    func testHidingCalendarsAppliesAcrossSources() async {
        system.storedEvents = [event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id)]
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService()
        online.resetCounts()

        service.toggleCalendar(Self.work)
        await service.settle()

        XCTAssertFalse(service.isEnabled(Self.work))
        XCTAssertTrue(service.isEnabled("home"))
        XCTAssertEqual(titles(on: 10, in: service), ["Dentist"])
        XCTAssertTrue(online.eventRequests.isEmpty)
    }

    func testAStoredSystemCalendarChoiceSurvives() async {
        // Written by the version before online accounts: raw EventKit ids.
        defaults.set(["home"], forKey: "calendar.enabledIDs")
        system.scriptedCalendars.append(.fake("birthdays", source: CalendarSourceID.eventKit))
        system.storedEvents = [
            event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id),
            event("Anna", day: 10, hour: 0, calendar: "birthdays", source: system.id),
        ]
        let service = await makeService([system])

        XCTAssertTrue(service.isEnabled("home"))
        XCTAssertFalse(service.isEnabled("birthdays"))
        XCTAssertEqual(titles(on: 10, in: service), ["Dentist"])
    }

    // MARK: Saving

    func testANewEventGoesToTheSourceOwningThePickedCalendar() async throws {
        let service = await makeService()
        let draft = EventDraft(title: "Review", calendarIdentifier: Self.work, start: march(12, 10), end: march(12, 11))

        try await service.save(draft: draft)

        XCTAssertEqual(online.savedDrafts.map(\.title), ["Review"])
        XCTAssertTrue(system.savedDrafts.isEmpty)
        XCTAssertEqual(service.selectedEvent?.title, "Review")
        XCTAssertEqual(titles(on: 12, in: service), ["Review"])
    }

    func testAnEditGoesToTheSourceOwningTheEvent() async throws {
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id, id: "acc1|e1")]
        let service = await makeService()
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)
        service.startEditing(standup)
        var draft = EventDraft(event: standup, calendar: calendar)
        draft.title = "Daily"

        try await service.save(draft: draft)

        XCTAssertEqual(online.savedDrafts.map(\.id), ["acc1|e1"])
        XCTAssertNil(service.editingEvent)
        XCTAssertEqual(titles(on: 10, in: service), ["Daily"])
    }

    func testARefusedSaveKeepsTheFormOpen() async {
        online.failure = .rejected("Quota exceeded")
        let service = await makeService()
        service.startCreating(on: march(12))
        let draft = EventDraft(title: "Review", calendarIdentifier: Self.work, start: march(12, 10), end: march(12, 11))

        do {
            try await service.save(draft: draft)
            XCTFail("the save should throw")
        } catch {
            XCTAssertEqual(error.calendarMessage, "Quota exceeded")
        }
        XCTAssertTrue(service.isCreating)
    }

    /// A refusal without a reason, or one of Pocket's own, reads in the
    /// app's language rather than as a log line.
    func testFailuresWithoutTheProvidersWordsReadAsPlainSentences() {
        let generic: [CalendarSourceError] = [
            .rejected(""), .eventNotFound, .noWritableCalendar, .changedElsewhere,
            .unavailable(.needsSignInAgain), .unavailable(.unreachable),
        ]
        let messages = generic.map(\.message)
        XCTAssertFalse(messages.contains(where: \.isEmpty))
        XCTAssertEqual(Set(messages).count, messages.count)
        XCTAssertEqual(CalendarSourceError.rejected("Quota exceeded").message, "Quota exceeded")
    }

    func testReadOnlyCalendarsAreMissingFromTheForm() async {
        online.scriptedCalendars.append(.fake("acc1|holidays", title: "Holidays", source: online.id, writable: false))
        let service = await makeService()

        XCTAssertTrue(service.calendars.contains { $0.id == "acc1|holidays" })
        XCTAssertEqual(service.writableCalendars.map(\.title), ["Home", "Work"])
    }

    func testDeletingRemovesTheOccurrenceFromItsSource() async throws {
        system.storedEvents = [event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id)]
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService()
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)
        service.open(standup)

        try await service.delete(standup)

        XCTAssertEqual(online.deletedEvents.map(\.title), ["Standup"])
        XCTAssertTrue(system.deletedEvents.isEmpty)
        XCTAssertNil(service.selectedEvent)
        XCTAssertEqual(titles(on: 10, in: service), ["Dentist"])
    }

    // MARK: Adding and removing sources

    func testAnAddedSourceShowsItsEvents() async {
        let service = await makeService([system])
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]

        service.addSource(online)
        await service.settle()

        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
    }

    /// Someone who once hid a calendar has a stored choice; a freshly
    /// connected account must still show its events straight away.
    func testANewlyConnectedAccountShowsItsCalendarsOverAStoredChoice() async {
        system.scriptedCalendars.append(.fake("gym", title: "Gym", source: system.id))
        defaults.set(["home"], forKey: "calendar.enabledIDs")
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        let service = await makeService([system])

        service.addSource(online, showingItsCalendars: true)
        await service.settle()

        XCTAssertTrue(service.isEnabled(Self.work))
        XCTAssertFalse(service.isEnabled("gym"))
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
        XCTAssertEqual(Set(defaults.array(forKey: "calendar.enabledIDs") as? [String] ?? []), ["home", Self.work])
    }

    func testRemovingASourceDropsItsCalendarsEventsAndVisibility() async {
        online.scriptedCalendars.append(.fake("acc1|team", title: "Team", source: online.id))
        online.storedEvents = [event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id)]
        system.storedEvents = [event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id)]
        let service = await makeService()
        service.toggleCalendar("acc1|team")
        await service.settle()

        service.removeSource(id: online.id)

        XCTAssertEqual(service.calendars.map(\.id), ["home"])
        XCTAssertEqual(titles(on: 10, in: service), ["Dentist"])
        XCTAssertEqual(service.enabledCalendarIDs, ["home"])
        XCTAssertEqual(defaults.array(forKey: "calendar.enabledIDs") as? [String], ["home"])
        XCTAssertNil(service.status(ofSource: online.id))
        await service.settle()
        XCTAssertEqual(titles(on: 10, in: service), ["Dentist"])
    }

    // MARK: Add calendar page

    /// An account added in System Settings lands in the Mac store; with the
    /// page open, Pocket says it is added, goes back to the calendar and
    /// shows it even over a stored choice.
    func testANewSystemCalendarWhileThePageIsOpenIsReportedAddedAndShown() async {
        system.scriptedCalendars.append(.fake("gym", title: "Gym", source: system.id))
        defaults.set(["home"], forKey: "calendar.enabledIDs")
        system.storedEvents = [event("Standup", day: 10, hour: 9, calendar: "google", source: system.id)]
        let service = await makeService([system])
        service.openAddCalendar()

        system.scriptedCalendars.append(.fake("google", title: "Google", source: system.id))
        system.storeChanged()
        await service.settle()

        XCTAssertTrue(service.calendarWasAdded)
        XCTAssertFalse(service.showsAddCalendar)
        XCTAssertTrue(service.isEnabled("google"))
        XCTAssertFalse(service.isEnabled("gym"))
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
    }

    func testANewSystemCalendarWithThePageClosedIsNotReported() async {
        defaults.set(["home"], forKey: "calendar.enabledIDs")
        let service = await makeService([system])

        system.scriptedCalendars.append(.fake("google", title: "Google", source: system.id))
        system.storeChanged()
        await service.settle()

        XCTAssertFalse(service.calendarWasAdded)
        XCTAssertFalse(service.isEnabled("google"))
        XCTAssertEqual(service.calendars.map(\.id).sorted(), ["google", "home"])
    }

    /// The module with access but no calendar shows the page by itself;
    /// the first calendar to land is the one just added.
    func testTheFirstCalendarOfAnEmptyModuleIsReportedAdded() async {
        system.scriptedCalendars = []
        let service = await makeService([system])
        XCTAssertTrue(service.showsAddCalendar)

        system.scriptedCalendars = [.fake("google", title: "Google", source: system.id)]
        system.storeChanged()
        await service.settle()

        XCTAssertTrue(service.calendarWasAdded)
        XCTAssertFalse(service.showsAddCalendar)
        XCTAssertEqual(service.calendars.map(\.id), ["google"])
    }

    /// Step one on the page lets the Mac's calendars in: they were there
    /// all along, so the page stays on the provider's steps.
    func testCalendarsLetInByThePermissionAreNotReportedAdded() async {
        system.status = .needsPermission
        let service = await makeService([system])
        XCTAssertTrue(service.showsAddCalendar)
        service.addCalendarProvider = .google

        await service.requestAccess()

        XCTAssertEqual(service.calendars.map(\.id), ["home"])
        XCTAssertFalse(service.calendarWasAdded)
        XCTAssertTrue(service.showsAddCalendar)
        XCTAssertEqual(service.addCalendarProvider, .google)
    }

    func testClosingThePageGoesBackToTheCalendar() async {
        let service = await makeService([system])
        service.openAddCalendar()
        service.addCalendarProvider = .yandex
        XCTAssertTrue(service.showsAddCalendar)

        service.closeAddCalendar()

        XCTAssertFalse(service.showsAddCalendar)
        XCTAssertNil(service.addCalendarProvider)
    }

    // MARK: Demo mode

    func testDemoModeLeavesRealSourcesAlone() async throws {
        defaults.set(["home"], forKey: "calendar.enabledIDs")
        let service = await makeService()
        system.resetCounts()
        online.resetCounts()
        let demoCalendar = CalendarInfo.fake("demo.work", title: "Demo", source: CalendarSourceID.demo)
        let demoEvent = event("Pitch", day: 10, hour: 11, calendar: "demo.work", source: CalendarSourceID.demo)

        service.enterDemo(calendars: [demoCalendar], events: [demoEvent])
        await service.settle()
        XCTAssertEqual(titles(on: 10, in: service), ["Pitch"])
        XCTAssertTrue(service.isEnabled("demo.work"))
        service.toggleCalendar("demo.work")
        service.toggleCalendar("demo.work")
        try await service.save(draft: EventDraft(
            title: "Demo call", calendarIdentifier: "demo.work", start: march(11, 9), end: march(11, 10)
        ))
        XCTAssertEqual(titles(on: 11, in: service), ["Demo call"])
        try await service.delete(demoEvent)
        await service.settle()
        XCTAssertEqual(titles(on: 10, in: service), [])

        XCTAssertEqual(system.callCount, 0)
        XCTAssertEqual(online.callCount, 0)
        XCTAssertEqual(defaults.array(forKey: "calendar.enabledIDs") as? [String], ["home"])

        service.exitDemo()
        await service.settle()
        XCTAssertEqual(service.enabledCalendarIDs, ["home"])
        XCTAssertEqual(service.calendars.map(\.id).sorted(), [Self.work, "home"])
    }

    func testThePermissionAnswerLandingInDemoAppliesOnExit() async {
        system.status = .needsPermission
        let service = await makeService([system])
        service.enterDemo(calendars: [], events: [])

        await service.requestAccess()
        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(service.calendars, [])

        service.exitDemo()
        await service.settle()
        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(service.calendars.map(\.id), ["home"])
    }
}
